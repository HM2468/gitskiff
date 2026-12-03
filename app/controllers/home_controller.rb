# frozen_string_literal: true

# The root for a signed-in user whom the authenticated root route did not
# catch (e.g. /index); visitors are sent to sign in by ApplicationController
class HomeController < ApplicationController
  def index
    redirect_to dashboard_path_for
  end
end
