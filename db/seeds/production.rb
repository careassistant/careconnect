# frozen_string_literal: true

# --- Catalog services -------------------------------------------------------
[
  {name: "Haircut", price: Money.new(200_00), commission_rate: 40},
  {name: "Face massage", price: Money.new(150_00), commission_rate: 40},
  {name: "Hair coloring", price: Money.new(400_00), commission_rate: 40}
].each do |attrs|
  Catalog::Service.find_or_create_by!(name: attrs[:name]) do |s|
    s.price           = attrs[:price]
    s.commission_rate = attrs[:commission_rate]
  end
end

# --- Catalog products -------------------------------------------------------
[
  {name: "Hair Gel", price: Money.new(100_00), sku: 'sku-hair-gel'},
  {name: "Pomade", price: Money.new(350_00), sku: 'sku-pomade'},
  {name: "Comb", price: Money.new(350_00), sku: 'sku-comb'},
  {name: "Shaving Cream", price: Money.new(150_00), sku: 'sku-shaving-cream'},
  {name: "Razer", price: Money.new(1_350_00), sku: 'sku-razer'}
].each do |attrs|
  Catalog::Product.find_or_create_by!(name: attrs[:name]) do |p|
    p.price = attrs[:price]
    p.sku = attrs[:sku]
  end
end

# --- Provider profiles ------------------------------------------------------
[
  {name: "Alice Cruz", birth_date: 28.years.ago.to_date},
  {name: "Carol Reyes", birth_date: 32.years.ago.to_date},
  {name: "Dan Lopez", birth_date: 35.years.ago.to_date}
].each do |attrs|
  profile = Provider::Profile.find_or_create_by!(name: attrs[:name]) do |p|
    p.birth_date = attrs[:birth_date]
  end
  profile.working_hours.setup_default_working_hours if profile.working_hours.empty?
end

# rubocop:disable Rails/Output
ap "--------------------------------------"
ap "Seeded #{Provider::Profile.count} providers, #{Catalog::Service.count} services, #{Catalog::Product.count} products"
ap "--------------------------------------"
# rubocop:enable Rails/Output

# --- Admin account (public schema) ------------------------------------------
$admin_email = ENV.fetch("SEED_ADMIN_EMAIL", "admin@#{Apartment::Tenant.current}.assistantai.care")
account = Account.find_or_initialize_by(email: $admin_email)
if account.new_record?
  $admin_password  = Hashids.new($admin_email, 32, Admin::CODE_CHARSET).encode(Time.zone.now.to_f)
  account.name     = ENV.fetch("SEED_ADMIN_NAME", "admin #{Apartment::Tenant.current}")
  account.password = $admin_password
  account.skip_confirmation!
  account.save!

  org = Organization.find_by!(tenant_name: Apartment::Tenant.current)
  affiliation = Affiliation.find_or_create_by!(account: account, organization: org)
  affiliation.roles.set!(:admin)

  # rubocop:disable Rails/Output
  ap "--------------------------------------"
  ap "Admin Account"
  ap "--------------------------------------"
  puts $admin_email.yellow
  puts $admin_password.purple
  ap "--------------------------------------"
  # rubocop:enable Rails/Output
end
