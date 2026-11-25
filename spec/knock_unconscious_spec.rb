# typed: false
# Ruby port of tests/test_knock_unconscious.py from the python engine
RSpec.describe 'Knock Unconscious (5e knockout rule)' do
  let(:session) { Natural20::Session.new }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim')
    @fighter = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    @goblin = session.npc(:goblin)
    @battle_map.place(0, 0, @fighter, 'G')
    @battle_map.place(1, 0, @goblin, 'g')
  end

  it 'default melee damage kills npc at zero' do
    @goblin.take_damage!(@goblin.hp)
    expect(@goblin.dead?).to be true
    expect(@goblin.unconscious?).to be false
  end

  it 'knockout leaves npc unconscious and stable' do
    @goblin.take_damage!(@goblin.hp, knock_unconscious: true)
    expect(@goblin.dead?).to be false
    expect(@goblin.unconscious?).to be true
    expect(@goblin.stable?).to be true
    expect(@goblin.hp).to eq 0
  end

  it 'knockout overrides massive damage' do
    @goblin.take_damage!(@goblin.max_hp * 3, knock_unconscious: true)
    expect(@goblin.dead?).to be false
    expect(@goblin.unconscious?).to be true
    expect(@goblin.stable?).to be true
  end

  it 'knockout makes pc stable at zero' do
    @fighter.take_damage!(@fighter.hp, knock_unconscious: true)
    expect(@fighter.dead?).to be false
    expect(@fighter.unconscious?).to be true
    expect(@fighter.stable?).to be true
  end

  it 'pc at zero without knockout is unstable' do
    @fighter.take_damage!(@fighter.hp)
    expect(@fighter.unconscious?).to be true
    expect(@fighter.stable?).to be false
  end

  it 'follow up hit on knocked out npc does not instant kill' do
    @goblin.take_damage!(@goblin.hp, knock_unconscious: true)
    @goblin.take_damage!(1)
    expect(@goblin.unconscious?).to be true
    expect(@goblin.dead?).to be false
    expect(@goblin.stable?).to be false
  end

  it 'objects ignore knockout' do
    chest = ItemLibrary::Object.new(@battle_map, { name: 'crate', max_hp: 5 })
    chest.take_damage!(5, knock_unconscious: true)
    expect(chest.dead?).to be true
    expect(chest.unconscious?).to be false
  end

  it 'melee attack can knock unconscious' do
    action = AttackAction.new(session, @fighter, :attack)
    action.using = 'rapier'
    expect(action.can_knock_unconscious?).to be true
  end

  it 'thrown and ranged cannot knock unconscious' do
    thrown = AttackAction.new(session, @fighter, :attack)
    thrown.using = 'rapier'
    thrown.thrown = true
    expect(thrown.can_knock_unconscious?).to be false

    bow = AttackAction.new(session, @fighter, :attack)
    bow.using = 'longbow'
    expect(bow.can_knock_unconscious?).to be false
  end

  it 'resolve gates knockout to melee' do
    srand(1000)
    @battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim')
    battle = Natural20::Battle.new(session, @battle_map)
    battle.add(@fighter, :a, position: [0, 0], token: 'G')
    battle.add(@goblin, :b, position: [1, 0], token: 'g')
    @fighter.reset_turn!(battle)

    action = AttackAction.new(session, @fighter, :attack)
    action.using = 'longbow'
    action.knock_unconscious = true
    action.resolve(session, @battle_map, battle: battle, target: @goblin)
    damage_items = action.result.select { |item| item[:type] == :damage }
    if damage_items.any?
      expect(damage_items.first[:knock_unconscious]).to be false
    end
    expect(action.can_knock_unconscious?).to be false
  end

  it 'to_h does not bake in knockout mode' do
    action = AttackAction.new(session, @fighter, :attack)
    action.using = 'rapier'
    payload = action.to_h
    expect(payload).not_to have_key(:knock_unconscious)
  end
end
