module PostgreSQLAddIndexWithClause
  def add_index(table_name, column_names, **options)
    with_options = options.delete(:with)
    return super unless with_options

    columns = Array(column_names).join(", ")
    index_name = options[:name] || self.index_name(table_name, column_names)
    using = options[:using] ? " USING #{options[:using]}" : ""
    with_str = with_options.map { |k, v| "#{k} = '#{v}'" }.join(", ")

    execute "CREATE INDEX #{index_name} ON #{table_name}#{using} (#{columns}) WITH (#{with_str});"
  end
end

ActiveRecord::ConnectionAdapters::PostgreSQLAdapter.prepend(PostgreSQLAddIndexWithClause)

module SchemaDumperWithClause
  private

  def index_parts(index)
    parts = super

    reloptions = @connection.query(<<~SQL).first&.first
      SELECT reloptions::text
      FROM pg_class
      WHERE relname = #{@connection.quote(index.name)}
        AND relkind = 'i'
    SQL

    if reloptions.present?
      opts = reloptions.delete("{}").split(",").filter_map do |pair|
        key, val = pair.split("=", 2)
        [key.strip.to_sym, val&.strip] if key.present? && val.present?
      end.to_h

      parts << "with: { #{opts.map { |k, v| "#{k}: #{v.inspect}" }.join(", ")} }" if opts.any?
    end

    parts
  end
end

ActiveRecord::SchemaDumper.prepend(SchemaDumperWithClause)

Rails.application.config.to_prepare do
  ActiveJob::ConfiguredJob.prepend(ApplicationJob::GoodJobHelper)
  ActiveSupport::Duration.prepend(
    Module.new do
      def strftime(format: "%H:%M")
        Time.at(to_i).utc.strftime(format)
      end
    end
  )
end
