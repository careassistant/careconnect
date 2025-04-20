Pry.config.pager       = false
Pry.config.prompt_name = "CareConnect"
Pry::Prompt.add(:care_connect, "Care Connect tenant") do |context, _nesting, pry_instance, sep|
  env_color = Rails.env.production? ? :red : :yellow
  format(
    "%<name>s %<context>s:%<tenant>s %<separator>s ",
    name: pry_instance.config.prompt_name.cyan,
    context: Pry.view_clip(context),
    tenant: Apartment::Tenant.current.send(env_color),
    separator: sep
  )
end

Pry.config.prompt = Pry::Prompt[:care_connect]
