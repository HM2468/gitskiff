module TeamBuiltinRoles
  extend ActiveSupport::Concern

  # Compute a shifted bit value for one resource and merge it into the
  # running permissions_1 / permissions_2 pair.
  #
  # resource      - Symbol matching a RESOURCE_OFFSETS key
  # user_actions  - actions from general/resident/admin rules (local scope)
  # global_actions- actions from general_function global rules
  # hide_actions  - actions from hide_function rules
  # p1, p2        - current accumulated values (mutated by reference via return)
  #
  # Returns [new_p1, new_p2].
  def apply_rule(resource, p1, p2, user_actions: [], global_actions: [], hide_actions: [])
    col, offset = TeamRoleRule.column_and_offset_for(resource)

    value = 0

    # general / resident / admin rules
    sections = [
      TeamRoleRule::RULES[:general_function][:resources][resource]&.dig(:general, :rules),
      TeamRoleRule::RULES[:resident_function][:resources][resource]&.dig(:rules),
      TeamRoleRule::RULES[:admin_function][:resources][resource]&.dig(:rules)
    ]
    user_actions.each do |action|
      sections.each do |ruleset|
        next unless ruleset&.dig(action, :value)
        value |= ruleset[action][:value]
      end
    end

    # global rules
    global_ruleset = TeamRoleRule::RULES[:general_function][:resources][resource]&.dig(:global, :rules)
    global_actions.each do |action|
      next unless global_ruleset&.dig(action, :value)&.nonzero?
      value |= global_ruleset[action][:value]
    end

    # hide rules
    hide_ruleset = TeamRoleRule::RULES[:hide_function][:resources][resource]&.dig(:rules)
    hide_actions.each do |action|
      next unless hide_ruleset&.dig(action, :value)
      value |= hide_ruleset[action][:value]
    end

    shifted = value << offset
    if col == :permissions_1
      p1 |= shifted
    else
      p2 |= shifted
    end
    [ p1, p2 ]
  end

  # Special helper for the :member resource because resident read and admin ops
  # occupy different sub-positions within permissions_2.
  # member.read (resident) is at RESOURCE_OFFSETS[:member] = p2[13].
  # Admin ops start at ADMIN_MEMBER_OFFSET = p2[14].
  def apply_member_rule(p2, resident_actions: [], admin_actions: [])
    _, resident_offset = TeamRoleRule.column_and_offset_for(:member)
    admin_offset = TeamRoleRule::ADMIN_MEMBER_OFFSET

    resident_val = 0
    resident_ruleset = TeamRoleRule::RULES[:resident_function][:resources][:member][:rules]
    resident_actions.each do |action|
      resident_val |= resident_ruleset[action][:value] if resident_ruleset[action]
    end

    admin_val = 0
    admin_ruleset = TeamRoleRule::RULES[:admin_function][:resources][:member][:rules]
    admin_actions.each do |action|
      admin_val |= admin_ruleset[action][:value] if admin_ruleset[action]
    end

    p2 |= (resident_val << resident_offset)
    p2 |= (admin_val << admin_offset)
    p2
  end

  def builtin_roles
    roles = []

    # -------------------------------------------------------------------------
    # contractor — read-only guest
    # -------------------------------------------------------------------------
    p1, p2 = 0, 0
    p1, p2 = apply_rule(:ticket,       p1, p2, user_actions: [ :read ], global_actions: [ :read ])
    p1, p2 = apply_rule(:repo,         p1, p2, user_actions: [ :read, :pull ])
    p1, p2 = apply_rule(:wiki,         p1, p2, user_actions: [ :read ], global_actions: [ :read ])
    p1, p2 = apply_rule(:pull_request, p1, p2, user_actions: [ :read ], global_actions: [ :read ])
    p1, p2 = apply_rule(:sprint,       p1, p2, user_actions: [ :read ], global_actions: [ :read ])
    roles << { name: 'Contractor', description: 'Read-only access to repositories, documents and tickets.',
               ident: TeamRole::CONTRACTOR, system_default: true, permissions_1: p1, permissions_2: p2 }

    # -------------------------------------------------------------------------
    # member — docs + tickets r/w, repos read-only
    # -------------------------------------------------------------------------
    p1, p2 = 0, 0
    p1, p2 = apply_rule(:ticket, p1, p2,
      user_actions: [ :read, :create, :modify_attr, :modify_main, :destroy ],
      global_actions: [ :read, :create ])
    p1, p2 = apply_rule(:repo, p1, p2,
      user_actions: [ :read, :pull ],
      global_actions: [ :read, :read_internal_source ])
    p1, p2 = apply_rule(:wiki, p1, p2,
      user_actions: [ :read, :create, :update, :destroy, :setting ],
      global_actions: [ :read, :create, :update ])
    p1, p2 = apply_rule(:pull_request, p1, p2,
      user_actions: [ :read, :create ],
      global_actions: [ :read, :create ])
    p1, p2 = apply_rule(:sprint, p1, p2,
      user_actions: [ :read, :create ],
      global_actions: [ :read, :create ])
    p2 = apply_member_rule(p2, resident_actions: [ :read ])
    p1, p2 = apply_rule(:statistic, p1, p2, user_actions: [ :read ])
    roles << { name: 'Member', description: 'Read/write access to documents and tickets. Read-only access to all repositories.',
               ident: TeamRole::MEMBER, system_default: true, permissions_1: p1, permissions_2: p2 }

    # -------------------------------------------------------------------------
    # developer — repos + docs full r/w, no team management
    # -------------------------------------------------------------------------
    p1, p2 = 0, 0
    p1, p2 = apply_rule(:ticket, p1, p2,
      user_actions: [ :read, :create, :modify_attr, :modify_main, :destroy ],
      global_actions: [ :read, :create, :modify_attr, :modify_main ])
    p1, p2 = apply_rule(:repo, p1, p2,
      user_actions: [ :read, :create, :setting, :pull, :push, :merge_pr ],
      global_actions: [ :read, :read_internal_source ])
    p1, p2 = apply_rule(:wiki, p1, p2,
      user_actions: [ :read, :create, :update, :destroy, :setting ],
      global_actions: [ :read, :create, :update, :destroy, :setting ])
    p1, p2 = apply_rule(:pull_request, p1, p2,
      user_actions: [ :read, :create, :modify, :merge ],
      global_actions: [ :read, :create, :modify, :merge ])
    p1, p2 = apply_rule(:sprint, p1, p2,
      user_actions:   [ :read, :create, :update, :destroy, :setting ],
      global_actions: [ :read, :create, :update, :destroy, :setting ])
    p2 = apply_member_rule(p2, resident_actions: [ :read ])
    p1, p2 = apply_rule(:statistic, p1, p2, user_actions: [ :read ])
    roles << { name: 'Developer', description: 'Read/write access to all repositories and documents. Cannot push to protected branches or perform team management operations.',
               ident: TeamRole::DEVELOPER, system_default: true, permissions_1: p1, permissions_2: p2 }

    # -------------------------------------------------------------------------
    # manager — full access, no change_role
    # -------------------------------------------------------------------------
    p1, p2 = 0, 0
    p1, p2 = apply_rule(:ticket, p1, p2,
      user_actions: [ :read, :create, :modify_attr, :modify_main, :destroy ],
      global_actions: [ :read, :create, :modify_attr, :modify_main, :destroy ])
    p1, p2 = apply_rule(:repo, p1, p2,
      user_actions: [ :read, :create, :setting, :pull, :push, :destroy, :merge_pr ],
      global_actions: [ :read, :create, :setting, :pull, :push, :destroy, :open_source, :read_internal_source, :merge_pr ])
    p1, p2 = apply_rule(:wiki, p1, p2,
      user_actions: [ :read, :create, :update, :destroy, :setting ],
      global_actions: [ :read, :create, :update, :destroy, :setting ])
    p2 = apply_member_rule(p2,
      resident_actions: [ :read ],
      admin_actions: [ :add_member, :add_other_team_member, :destroy, :setting ])
    p1, p2 = apply_rule(:statistic, p1, p2, user_actions: [ :read ])
    p1, p2 = apply_rule(:log,           p1, p2, user_actions: [ :read ])

    p1, p2 = apply_rule(:git_lfs,       p1, p2, user_actions: [ :read ])
    p1, p2 = apply_rule(:hook,          p1, p2, user_actions: [ :read, :setting ])
    p1, p2 = apply_rule(:key,           p1, p2, user_actions: [ :read, :setting ])
    p1, p2 = apply_rule(:ticket_category, p1, p2, user_actions: [ :read, :setting ])
    p1, p2 = apply_rule(:automation,    p1, p2, user_actions: [ :read, :setting ])
    p1, p2 = apply_rule(:label_manage,  p1, p2, user_actions: [ :read, :setting ])
    p1, p2 = apply_rule(:info,          p1, p2, user_actions: [ :read, :setting ])
    p1, p2 = apply_rule(:role,          p1, p2, user_actions: [ :read ])
    p1, p2 = apply_rule(:pull_request,  p1, p2,
      user_actions:   [ :read, :create, :modify, :merge, :close ],
      global_actions: [ :read, :create, :modify, :merge, :close ])
    p1, p2 = apply_rule(:sprint, p1, p2,
      user_actions:   [ :read, :create, :update, :destroy, :setting ],
      global_actions: [ :read, :create, :update, :destroy, :setting ])

    p1, p2 = apply_rule(:team,          p1, p2, hide_actions: [ :admin ])
    roles << { name: 'Manager', description: 'Full read/write access to all team resources and management. Cannot promote members to Manager or Owner.',
               ident: TeamRole::MANAGER, system_default: true, permissions_1: p1, permissions_2: p2 }

    # -------------------------------------------------------------------------
    # owner — all permissions
    # -------------------------------------------------------------------------
    p1, p2 = 0, 0
    p1, p2 = apply_rule(:ticket, p1, p2,
      user_actions: [ :read, :create, :modify_attr, :modify_main, :destroy ],
      global_actions: [ :read, :create, :modify_attr, :modify_main, :destroy ])
    p1, p2 = apply_rule(:repo, p1, p2,
      user_actions: [ :read, :create, :setting, :pull, :push, :destroy, :merge_pr ],
      global_actions: [ :read, :create, :setting, :pull, :push, :destroy, :open_source, :read_internal_source, :merge_pr ])
    p1, p2 = apply_rule(:wiki, p1, p2,
      user_actions: [ :read, :create, :update, :destroy, :setting ],
      global_actions: [ :read, :create, :update, :destroy, :setting ])
    p2 = apply_member_rule(p2,
      resident_actions: [ :read ],
      admin_actions: [ :add_member, :add_other_team_member, :destroy, :setting, :change_role ])
    p1, p2 = apply_rule(:statistic, p1, p2, user_actions: [ :read ])
    p1, p2 = apply_rule(:log,           p1, p2, user_actions: [ :read ])

    p1, p2 = apply_rule(:git_lfs,       p1, p2, user_actions: [ :read ])
    p1, p2 = apply_rule(:hook,          p1, p2, user_actions: [ :read, :setting ])
    p1, p2 = apply_rule(:key,           p1, p2, user_actions: [ :read, :setting ])
    p1, p2 = apply_rule(:ticket_category, p1, p2, user_actions: [ :read, :setting ])
    p1, p2 = apply_rule(:automation,    p1, p2, user_actions: [ :read, :setting ])
    p1, p2 = apply_rule(:label_manage,  p1, p2, user_actions: [ :read, :setting ])
    p1, p2 = apply_rule(:info,          p1, p2, user_actions: [ :read, :setting ])
    p1, p2 = apply_rule(:role,          p1, p2, user_actions: [ :read, :setting, :export ])
    p1, p2 = apply_rule(:pull_request,  p1, p2,
      user_actions:   [ :read, :create, :modify, :merge, :close ],
      global_actions: [ :read, :create, :modify, :merge, :close ])
    p1, p2 = apply_rule(:sprint, p1, p2,
      user_actions:   [ :read, :create, :update, :destroy, :setting ],
      global_actions: [ :read, :create, :update, :destroy, :setting ])

    p1, p2 = apply_rule(:team,          p1, p2, hide_actions: [ :admin ])
    roles << { name: 'Owner', description: 'Has all permissions within the team. There is only one Owner per team.',
               ident: TeamRole::OWNER, system_default: true, permissions_1: p1, permissions_2: p2 }

    roles
  end
end
