# frozen_string_literal: true

# Pages under /:username/home/* are private to their owner.
module UserHomeNamespace
  extend ActiveSupport::Concern

  included do
    before_action :authenticate_user!
    before_action :set_user_namespace
  end

  private

  def set_user_namespace
    @user = User.find_by(username: params[:namespace])
    return render_404 unless @user
    render_403 unless @user == current_user
  end
end
