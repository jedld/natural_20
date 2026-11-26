# typed: false
# Ruby port of tests/test_targeting_range.py
RSpec.describe 'Targeting range' do
  helper = Class.new { include Natural20::Weapons }
  let(:weapons) { helper.new }
  let(:session) { instance_double(Natural20::Session) }

  before do
    String.disable_colorization true
    Natural20::EventManager.clear
  end

  it 'resolve targeting range from weapon name' do
    allow(session).to receive(:load_weapon).with('unarmed_attack')
                                           .and_return({ range: 5, type: 'melee_attack' })
    spec = { type: 'select_target', weapon: 'unarmed_attack', target_types: [:enemies] }
    expect(weapons.resolve_targeting_range_ft(session, spec)).to eq 5
  end

  it 'defaults for missing range' do
    spec = { type: 'select_target', target_types: [:enemies] }
    expect(weapons.resolve_targeting_range_ft(session, spec, default: 5)).to eq 5
  end

  it 'compute_max_weapon_range for param dict without range' do
    allow(session).to receive(:load_weapon).with('unarmed_attack').and_return({ range: 5 })
    spec = { type: 'select_target', weapon: 'unarmed_attack' }
    expect(weapons.compute_max_weapon_range(session, spec)).to eq 5
  end
end
