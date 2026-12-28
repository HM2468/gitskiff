source 'https://rubygems.org'
git_source(:github) { |repo| "https://github.com/#{repo}.git" }
ruby '4.0.10'
gem 'rails', '~> 8.1.0'
gem 'puma'
# Boot-time cache, required by config/boot.rb in every environment
gem 'bootsnap', require: false
gem 'rack'
gem 'nokogiri'
gem 'pg'
gem 'rails-i18n'
gem 'devise'
gem 'doorkeeper'
gem 'aws-sdk-s3'
gem 'rack-utf8_sanitizer'
gem 'batch-loader'
gem 'grpc'
gem 'google-protobuf'
gem 'rouge'
gem 'charlock_holmes'
gem 'sshkey'
gem 'gpgme'
gem 'kaminari'
gem 'alba'
gem 'commonmarker'
gem 'sanitize'
gem 'addressable'
gem 'aasm'
gem 'sidekiq'
gem 'sidekiq-cron'
gem 'redis'
gem 'rubyzip'
gem 'ostruct'
gem 'rack-cors'
gem 'bitfields'
gem 'pundit'
# frontend
gem 'turbo-rails'
gem 'stimulus-rails'
gem 'importmap-rails'
gem 'propshaft'

# CSS build (bin/rails tailwindcss:watch, and tailwindcss:build hooked into
# assets:precompile). Production never loads it: the rails image precompiles
# with RAILS_GROUPS=assets in a build stage and ships only the output, without
# the gem and its ~110 MB compiler binary.
group :development, :assets do
  gem 'tailwindcss-rails'
end

group :development do
  gem 'rubocop-rails-omakase'
  gem 'foreman'
  gem 'bullet'
  gem 'annotaterb'
  gem 'rubocop'
  gem 'i18n-tasks'
  gem 'erb_lint', '~> 0.9.0'
  # protoc for script/gitaly-generate-ruby-proto. Pinned: its version shapes the
  # generated stubs in lib/gitaly/proto, so bump it only together with a
  # regeneration. The gem ships only binaries (no lib/), so it is never required.
  gem 'grpc-tools', '1.85.0', require: false
end

group :development, :test do
  gem 'dotenv-rails'
  gem 'pry-rails'
  # API v2 e2e tests: validate responses against the OpenAPI 3.1 document
  gem 'json_schemer', require: false
end

# Gems without a release for 2+ years (checked 2026-10-12), to revisit later:
# - bitfields 0.14.0 (2020-01): bit flags on Email / Repo / PullRequest; could
#   become a small concern if only the basic accessors are used
# - kaminari 1.2.2 (2021-12): stable and used app-wide; keep
# - sshkey 3.0.0 (2023-08): SSH public key parsing in Key; small scope, keep
# Near 2 years, fine for now: charlock_holmes (2024-07), pry-rails (2024-06),
# stimulus-rails (2024-08)
