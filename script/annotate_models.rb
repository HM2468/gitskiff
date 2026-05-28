#!/usr/bin/env ruby
# Syncs database schema comments into model files using annotaterb.
#
# Usage:
#   rvm-auto-ruby scripts/annotate_models.rb           # annotate all models
#   rvm-auto-ruby scripts/annotate_models.rb --frozen  # dry-run, exit non-zero if changes needed

root = File.expand_path('..', __dir__)
Dir.chdir(root)

args = [
  'models',
  '--model-dir', 'app/models',
  '-e', 'tests,fixtures,factories,serializers',
  '--position-in-class', 'before',
  '--show-indexes',
  *ARGV
]

exec('bundle', 'exec', 'annotaterb', *args)
