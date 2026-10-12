source 'https://rubygems.org'
git_source(:github) { |repo| "https://github.com/#{repo}.git" }
ruby '4.0.2'

# Gems without a release for 2+ years (checked 2026-10-12), to revisit later:
# - bitfields 0.14.0 (2020-01): bit flags on Email / Repo / PullRequest; could
#   become a small concern if only the basic accessors are used
# - kaminari 1.2.2 (2021-12): stable and used app-wide; keep
# - gemoji 4.1.0 (2023-03): emoji data for Banzai EmojiFilter; keep, misses newer
#   emoji. EmojiFilter scans Emoji.all per match, use Emoji.find_by_alias instead
# - sshkey 3.0.0 (2023-08): SSH public key parsing in Key; small scope, keep
# - better_errors 2.10.1 (2023-06, dev only): can drop together with
#   binding_of_caller, the default Rails error page is enough
# Near 2 years, fine for now: charlock_holmes (2024-07), pry-rails (2024-06),
# stimulus-rails (2024-08)

gem 'rails', '~> 8.1.0'
gem 'puma'
gem 'rack'
gem 'nokogiri'
gem 'activerecord-import'
gem 'pg'
gem 'rails-i18n'
gem 'devise'
gem 'doorkeeper'
gem 'aws-sdk-s3'
gem 'rack-utf8_sanitizer'
gem 'batch-loader'
gem 'grpc'
gem 'google-protobuf'
gem 'gitaly', path: './vendor/gems/gitaly'
gem 'rouge'
gem 'github-linguist'
gem 'charlock_holmes'
gem 'sshkey'
gem 'gpgme'
gem 'kaminari'
gem 'alba'
gem 'commonmarker'
gem 'html-pipeline', '~> 2.14'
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
gem 'gemoji'
# frontend
gem 'turbo-rails'
gem 'stimulus-rails'
gem 'importmap-rails'
gem 'propshaft'
gem 'tailwindcss-rails'

group :development do
  gem 'rubocop-rails-omakase'
  gem 'foreman'
  gem 'better_errors'
  gem 'binding_of_caller'
  gem 'bullet'
  gem 'annotaterb'
  gem 'rubocop'
  gem 'i18n-tasks'
  gem 'bootsnap', require: false
end

group :development, :test do
  gem 'dotenv-rails'
  gem 'pry-rails'
  # API v2 e2e tests: validate responses against the OpenAPI 3.1 document
  gem 'json_schemer', require: false
end
