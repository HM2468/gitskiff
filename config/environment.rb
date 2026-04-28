# Load the Rails application.
require File.expand_path('../application', __FILE__)

# Initialize the Rails application.
Gitskiff::Application.initialize!

ActionView::Base.field_error_proc = Proc.new do |html_tag, instance|
  html_tag.html_safe
end

# Avoid autoload ticket such as 'Mail::Parsers::AddressStruct'
# https://github.com/mikel/mail/tickets/912#ticketcomment-214850355
Mail.eager_autoload!
