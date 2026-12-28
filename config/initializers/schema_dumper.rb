# Keeps db/schema.rb identical across machines (lib/gitskiff/schema_canonicalizer.rb)
require Rails.root.join('lib/gitskiff/schema_canonicalizer').to_s

ActiveSupport.on_load(:active_record) do
  ActiveRecord::SchemaDumper.prepend(Gitskiff::SchemaCanonicalizer::Dumper)
end
