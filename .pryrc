Pry.config.pager       = false
Pry.config.prompt_name = "CareConnect"
Pry::Prompt.add(:care_connect, "Care Connect tenant") do |context, _nesting, pry_instance, sep|
  env_color = Rails.env.production? ? :red : :yellow
  full_context = Pry.view_clip(context).to_s
  trimmed_context = full_context.length > 50 ? "...#{full_context[-47..]}" : full_context

  format(
    "%<name>s %<context>s:%<tenant>s %<separator>s ",
    name: pry_instance.config.prompt_name.cyan,
    context: trimmed_context,
    tenant: Apartment::Tenant.current.send(env_color),
    separator: sep
  )
end

Pry.config.prompt = Pry::Prompt[:care_connect]
