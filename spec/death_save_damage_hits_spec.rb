# typed: false
# Ruby port of tests/test_death_save_damage_hits.py (PHB 2014/2024).
RSpec.describe 'Death save damage hits' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    Natural20::DieRoll.clear_fudges
  end

  after do
    Natural20::DieRoll.clear_fudges
  end

  def setup_battle(seed, foe_dx: 1)
    srand(seed)
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim_objects')
    @battle = Natural20::Battle.new(session, @battle_map)
    @pc = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    @battle.add(@pc, :a, position: [2, 6])
    @goblin = session.npc(:goblin)
    @battle.add(@goblin, :b, position: [2 + foe_dx, 6])
    @battle.start
    @pc.reset_turn!(@battle)
    @goblin.reset_turn!(@battle)

    # Toughen the PC so a goblin crit stays under the massive-damage threshold.
    @pc.properties[:max_hp] = 60
    @pc.instance_variable_set(:@hp, 60)
    @pc.take_damage!(60, battle: @battle, damage_type: 'slashing')
    allow(@pc).to receive(:armor_class).and_return(1)
  end

  def hit(nat, using: 'Scimitar', ac: 1)
    action = AttackAction.new(session, @goblin, :attack)
    action.using = using
    allow(action).to receive(:effective_ac).and_return([ac, 0])
    Natural20::DieRoll.fudge(nat)
    action.resolve(session, @battle_map, battle: @battle, target: @pc)
    @battle.commit(action)
    Natural20::DieRoll.unfudge
    action
  end

  it 'drop to zero itself costs no failure' do
    setup_battle(11)
    expect(@pc.hp).to eq 0
    expect(@pc.unconscious?).to be true
    expect(@pc.death_fails).to eq 0
    expect(@pc.dead?).to be false
  end

  it 'melee hit within five feet auto crits and costs two failures' do
    setup_battle(21)
    action = hit(19)
    damage_item = action.result.find { |r| r[:type] == :damage }
    expect(damage_item[:critical]).to be true
    expect(@pc.death_fails).to eq 2
    expect(@pc.dead?).to be false
  end

  it 'second melee hit reaches three failures and kills' do
    setup_battle(21)
    hit(19)
    # nat 3 still auto-crits within 5 ft; 2+2 failures reaches three.
    hit(3)
    expect(@pc.dead?).to be true
    expect(@pc.attributes[:death_info][:cause]).to eq 'damage_while_dying'
  end

  it 'miss on downed creature costs no failure' do
    setup_battle(12)
    hit(3, ac: 999)
    expect(@pc.death_fails).to eq 0
    expect(@pc.dead?).to be false
  end

  it 'ranged hit beyond five feet costs only one failure' do
    setup_battle(13, foe_dx: 3)
    expect(@battle_map.distance(@goblin, @pc) * @battle_map.feet_per_grid).to be > 5
    action = hit(19, using: 'Shortbow')
    damage_item = action.result.find { |r| r[:type] == :damage }
    expect(damage_item[:critical]).to be false
    expect(@pc.death_fails).to eq 1
    expect(@pc.dead?).to be false
  end

  it 'massive damage kills instantly' do
    setup_battle(11)
    # A stock 10 HP PC crit-struck by a goblin takes damage >= its max HP.
    @pc.properties[:max_hp] = 10
    Natural20::DieRoll.fudge(6, 6)
    hit(19)
    expect(@pc.dead?).to be true
    expect(@pc.attributes[:death_info][:cause]).to eq 'massive_damage'
  end
end
