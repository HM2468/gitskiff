module TeamBuiltinRoles
  extend ActiveSupport::Concern

  # Compute a rule integer from symbolic action lists so builtin_roles never
  # contains magic integers. user_actions maps to general/resident/admin rules;
  # global_actions maps to global rules within general_function.
  def compute_rule(resource, user_actions: [], global_actions: [], hide_actions: [])
    value = 0
    sections = [
      TeamRoleRule::RULES[:general_function][:resources][resource]&.dig(:general, :rules),
      TeamRoleRule::RULES[:resident_function][:resources][resource]&.dig(:rules),
      TeamRoleRule::RULES[:admin_function][:resources][resource]&.dig(:rules),
    ]
    user_actions.each do |action|
      sections.each do |ruleset|
        next unless ruleset&.dig(action, :value)
        value |= ruleset[action][:value]
      end
    end

    global_ruleset = TeamRoleRule::RULES[:general_function][:resources][resource]&.dig(:global, :rules)
    global_actions.each do |action|
      next unless global_ruleset&.dig(action, :value)
      value |= global_ruleset[action][:value]
    end

    hide_ruleset = TeamRoleRule::RULES[:hide_function][:resources][resource]&.dig(:rules)
    hide_actions.each do |action|
      next unless hide_ruleset&.dig(action, :value)
      value |= hide_ruleset[action][:value]
    end

    value
  end

  def builtin_roles
    [
      # ----- contractor (read-only guest / outsourced) -----
      {
        name: 'Contractor',
        description: 'Read-only access to repositories, documents and tickets. Cannot view member list or perform any write operations.',
        ident: TeamRole::CONTRACTOR,
        automation_rule: 0,
        event_rule: compute_rule(:event, user_actions: [:read]),
        ticket_rule: compute_rule(:ticket, user_actions: [:read], global_actions: [:read]),
        pull_request_rule: compute_rule(:pull_request, user_actions: [:read]),
        repo_rule: compute_rule(:repo, user_actions: [:read, :pull]),
        doc_rule: compute_rule(:doc, user_actions: [:read], global_actions: [:read]),
        member_rule: 0,
        statistic_rule: 0,
        log_rule: 0,
        emergency_log_rule: 0,
        git_lfs_rule: 0,
        order_rule: 0,
        hook_rule: 0,
        key_rule: 0,
        ticket_type_status_rule: 0,
        automation_rule: 0,
        label_manage_rule: 0,
        info_rule: 0,
        role_rule: 0,
        emergency_rule: 0,
        security_rule: 0,
        notice_rule: 0,
        message_rule: 0,
        access_rule: 0,
        ip_restrictions_rule: 0,
        system_default: true
      },
      # ----- member (docs + tickets r/w, repos read-only) -----
      {
        name: 'Member',
        description: 'Read/write access to documents and tickets. Read-only access to all repositories.',
        ident: TeamRole::MEMBER,
        automation_rule: 0,
        event_rule: compute_rule(:event, user_actions: [:read]),
        ticket_rule: compute_rule(:ticket,
          user_actions: [:read, :create, :modify_attr, :modify_main, :destroy],
          global_actions: [:read, :create]),
        pull_request_rule: compute_rule(:pull_request, user_actions: [:read]),
        repo_rule: compute_rule(:repo,
          user_actions: [:read, :pull],
          global_actions: [:read, :read_internal_source]),
        doc_rule: compute_rule(:doc,
          user_actions: [:read, :create, :update, :destroy, :setting],
          global_actions: [:read, :create, :update]),
        member_rule: compute_rule(:member, user_actions: [:read]),
        statistic_rule: compute_rule(:statistic, user_actions: [:read]),
        log_rule: 0,
        emergency_log_rule: 0,
        git_lfs_rule: 0,
        order_rule: 0,
        hook_rule: 0,
        key_rule: 0,
        ticket_type_status_rule: 0,
        label_manage_rule: 0,
        info_rule: 0,
        role_rule: 0,
        emergency_rule: 0,
        security_rule: 0,
        notice_rule: 0,
        message_rule: 0,
        access_rule: 0,
        ip_restrictions_rule: 0,
        system_default: true
      },
      # ----- developer (repos + docs full r/w, no team management) -----
      {
        name: 'Developer',
        description: 'Read/write access to all repositories and documents. Cannot push to protected branches or perform team management operations.',
        ident: TeamRole::DEVELOPER,
        automation_rule: 0,
        event_rule: compute_rule(:event, user_actions: [:read]),
        ticket_rule: compute_rule(:ticket,
          user_actions: [:read, :create, :modify_attr, :modify_main, :destroy],
          global_actions: [:read, :create, :modify_attr, :modify_main]),
        pull_request_rule: compute_rule(:pull_request,
          user_actions: [:read, :create, :modify, :close, :merge],
          global_actions: [:read, :create, :modify, :close, :merge]),
        repo_rule: compute_rule(:repo,
          user_actions: [:read, :create, :setting, :pull, :push, :merge_pr],
          global_actions: [:read, :read_internal_source]),
        doc_rule: compute_rule(:doc,
          user_actions: [:read, :create, :update, :destroy, :setting],
          global_actions: [:read, :create, :update, :destroy, :setting]),
        member_rule: compute_rule(:member, user_actions: [:read]),
        statistic_rule: compute_rule(:statistic, user_actions: [:read]),
        log_rule: 0,
        emergency_log_rule: 0,
        git_lfs_rule: 0,
        order_rule: 0,
        hook_rule: 0,
        key_rule: 0,
        ticket_type_status_rule: 0,
        label_manage_rule: 0,
        info_rule: 0,
        role_rule: 0,
        emergency_rule: 0,
        security_rule: 0,
        notice_rule: 0,
        message_rule: 0,
        access_rule: 0,
        ip_restrictions_rule: 0,
        system_default: true
      },
      # ----- manager (full team access, cannot change_role to manager/owner) -----
      {
        name: 'Manager',
        description: 'Full read/write access to all team resources and management. Cannot promote members to Manager or Owner.',
        ident: TeamRole::MANAGER,
        automation_rule: compute_rule(:automation, user_actions: [:read, :setting]),
        event_rule: compute_rule(:event, user_actions: [:read], global_actions: [:read]),
        ticket_rule: compute_rule(:ticket,
          user_actions: [:read, :create, :modify_attr, :modify_main, :destroy],
          global_actions: [:read, :create, :modify_attr, :modify_main, :destroy]),
        pull_request_rule: compute_rule(:pull_request,
          user_actions: [:read, :create, :modify, :merge, :close],
          global_actions: [:read, :create, :modify, :merge, :close]),
        repo_rule: compute_rule(:repo,
          user_actions: [:read, :create, :setting, :pull, :push, :destroy, :merge_pr],
          global_actions: [:read, :create, :setting, :pull, :push, :destroy, :open_source, :read_internal_source, :merge_pr]),
        doc_rule: compute_rule(:doc,
          user_actions: [:read, :create, :update, :destroy, :setting],
          global_actions: [:read, :create, :update, :destroy, :setting]),
        member_rule: compute_rule(:member,
          user_actions: [:read, :add_member, :add_other_team_member, :destroy, :setting, :create_group, :manage_group]),
        statistic_rule: compute_rule(:statistic, user_actions: [:read]),
        log_rule: compute_rule(:log, user_actions: [:read]),
        emergency_log_rule: compute_rule(:emergency_log, user_actions: [:read]),
        git_lfs_rule: compute_rule(:git_lfs, user_actions: [:read]),
        order_rule: compute_rule(:access, user_actions: [:read]),
        hook_rule: compute_rule(:hook, user_actions: [:read, :setting]),
        key_rule: compute_rule(:key, user_actions: [:read, :setting]),
        ticket_type_status_rule: compute_rule(:ticket_type_status, user_actions: [:read, :setting]),
        label_manage_rule: compute_rule(:label_manage, user_actions: [:read, :setting]),
        info_rule: compute_rule(:info, user_actions: [:read, :setting]),
        role_rule: compute_rule(:role, user_actions: [:read]),
        emergency_rule: compute_rule(:emergency, user_actions: [:read, :setting]),
        security_rule: compute_rule(:security, user_actions: [:read, :setting]),
        notice_rule: compute_rule(:notice, user_actions: [:read, :create]),
        message_rule: compute_rule(:message, user_actions: [:read, :create]),
        access_rule: 1,
        ip_restrictions_rule: compute_rule(:ip_restrictions, user_actions: [:read, :read_repo, :update_repo]),
        system_default: true,
        team_rule: compute_rule(:team, hide_actions: [:admin])
      },
      # ----- owner (all permissions, unique per team) -----
      {
        name: 'Owner',
        description: 'Has all permissions within the team. There is only one Owner per team. Ownership can only be transferred by the Owner themselves.',
        ident: TeamRole::OWNER,
        automation_rule: compute_rule(:automation, user_actions: [:read, :setting]),
        event_rule: compute_rule(:event, user_actions: [:read], global_actions: [:read]),
        ticket_rule: compute_rule(:ticket,
          user_actions: [:read, :create, :modify_attr, :modify_main, :destroy],
          global_actions: [:read, :create, :modify_attr, :modify_main, :destroy]),
        pull_request_rule: compute_rule(:pull_request,
          user_actions: [:read, :create, :modify, :merge, :close],
          global_actions: [:read, :create, :modify, :merge, :close]),
        repo_rule: compute_rule(:repo,
          user_actions: [:read, :create, :setting, :pull, :push, :destroy, :merge_pr],
          global_actions: [:read, :create, :setting, :pull, :push, :destroy, :open_source, :read_internal_source, :merge_pr]),
        doc_rule: compute_rule(:doc,
          user_actions: [:read, :create, :update, :destroy, :setting],
          global_actions: [:read, :create, :update, :destroy, :setting]),
        member_rule: compute_rule(:member,
          user_actions: [:read, :add_member, :add_other_team_member, :destroy, :setting, :create_group, :manage_group, :change_role]),
        statistic_rule: compute_rule(:statistic, user_actions: [:read]),
        log_rule: compute_rule(:log, user_actions: [:read]),
        emergency_log_rule: compute_rule(:emergency_log, user_actions: [:read]),
        git_lfs_rule: compute_rule(:git_lfs, user_actions: [:read]),
        order_rule: compute_rule(:access, user_actions: [:read]),
        hook_rule: compute_rule(:hook, user_actions: [:read, :setting]),
        key_rule: compute_rule(:key, user_actions: [:read, :setting]),
        ticket_type_status_rule: compute_rule(:ticket_type_status, user_actions: [:read, :setting]),
        label_manage_rule: compute_rule(:label_manage, user_actions: [:read, :setting]),
        info_rule: compute_rule(:info, user_actions: [:read, :setting]),
        role_rule: compute_rule(:role, user_actions: [:read, :setting, :export]),
        emergency_rule: compute_rule(:emergency, user_actions: [:read, :setting]),
        security_rule: compute_rule(:security, user_actions: [:read, :setting]),
        notice_rule: compute_rule(:notice, user_actions: [:read, :create]),
        message_rule: compute_rule(:message, user_actions: [:read, :create]),
        access_rule: 1,
        ip_restrictions_rule: compute_rule(:ip_restrictions, user_actions: [:read, :read_repo, :update_repo]),
        system_default: true,
        team_rule: compute_rule(:team, hide_actions: [:admin])
      }
    ]
  end
end
