# typed: false
# Ruby port of the engine-side tests in tests/test_roll_initiative_validation.py
# (the webapp blueprint validation tests live with the python web layer).
RSpec.describe 'Roll initiative validation (opposing groups)' do
  let(:session) { Natural20::Session.new }

  def make_battle
    battle_map = Natural20::BattleMap.new(session, 'fixtures/battle_sim_objects')
    [battle_map, Natural20::Battle.new(session, battle_map)]
  end

  it 'battle opponents of standard factions' do
    _map, battle = make_battle
    fighter = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    npc = session.npc(:goblin, { name: 'enemy' })

    battle.add(fighter, :a)
    battle.add(npc, :b)

    expect(battle.opponents_of(fighter)).to include(npc)
    expect(battle.opponents_of(npc)).to include(fighter)
  end

  it 'same group no opponents' do
    _map, battle = make_battle
    fighter1 = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    fighter2 = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_mage.yml'))

    battle.add(fighter1, :a)
    battle.add(fighter2, :a)

    expect(battle.opponents_of(fighter1)).to eq []
  end

  it 'build_opposing_groups default' do
    opposing = Natural20::Battle.build_opposing_groups(session)
    expect(opposing).to have_key(:a)
    expect(opposing).to have_key(:b)
  end

  it 'validate raises when no opponents' do
    _map, battle = make_battle
    fighter1 = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    fighter2 = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_mage.yml'))

    battle.add(fighter1, :a)
    battle.add(fighter2, :a)
    battle.start

    expect { battle.validate_opposing_groups! }
      .to raise_error(RuntimeError, /opposing entity group/)
  end

  it 'validate passes when opponents exist' do
    _map, battle = make_battle
    fighter = Natural20::PlayerCharacter.load(session, File.join('fixtures', 'high_elf_fighter.yml'))
    npc = session.npc(:goblin, { name: 'enemy' })

    battle.add(fighter, :a)
    battle.add(npc, :b)
    battle.start

    expect { battle.validate_opposing_groups! }.not_to raise_error
  end
end
