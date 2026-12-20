module UserHelper
  COLOR_SCHEMES = {
    1 => 'white',
    2 => 'black',
    3 => 'solarized-dark',
    4 => 'monokai'
  }
  COLOR_SCHEMES.default = 'white'

  def user_data(user, **_opts)
    user = User.find_by_id(user) if user.is_a?(Integer)
    return if user.blank?

    {
      id: user.id,
      name: user.display_name,
      nickname: user.display_name,
      username: user.username,
      avatar_url: '',
      path: user_profile_path(user),
      is_admin: user.admin_role?,
      color_scheme_class: user_color_scheme_class,
      block: user.blocked?
    }
  end

  alias_method :expose_user_data, :user_data


  def user_page_title(scope = nil)
    title = "#{@user.display_name} (#{@user.username})" if @user.is_a?(User)
    title = "#{scope} - #{title}" if scope.present?
    title
  end

  def user_color_scheme_class
    COLOR_SCHEMES[1]
  end

  def user_profile_i18n_data
    html_escape(feed_i18n_hash.merge(
      no_contributions:    t('users.profile.no_contributions'),
      load_failed:         t('common.load_failed'),
      activity_load_failed: t('common.errors.activity_load_failed'),
      no_activity:         t('users.profile.no_activity'),
      loading:             t('users.profile.loading'),
      less:                t('users.profile.contribution_less'),
      more:                t('users.profile.contribution_more'),
      contributions_count: t('users.profile.contributions_count'),
      contribution_tip:    t('users.profile.contribution_tip'),
      # 13-slot array from rails-i18n (nil first) for the heatmap month axis
      months:              t('date.abbr_month_names'),
      longest_streak:      t('users.profile.longest_streak'),
      current_streak:      t('users.profile.current_streak'),
      days:                t('users.profile.days'),
      times:               t('users.profile.times'),
    ).to_json)
  end
end
