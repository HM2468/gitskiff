# frozen_string_literal: true

# Backward-compatibility shim. ServiceResponse is now defined in infra/response.rb.
# This file exists only to maintain the original load path during migration.
# It will be removed in Phase 8 once all callers reference ServiceResponse directly.
#
# ServiceResponse is autoloaded via infra/response.rb (Zeitwerk collapse makes it
# visible at the top-level constant, no explicit require needed).
