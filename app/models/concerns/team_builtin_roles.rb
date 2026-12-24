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

  # The six shared system roles with their content bits (permissions_1 /
  # permissions_2) and their repository tier (repo_access_level, one RepoMember
  # level; the contractor holds No access, 0). db/seeds/003_team_roles.rb
  # repeats the computed values as literals — a unit test pins both together.
  def builtin_roles
    roles = []

    # -------------------------------------------------------------------------
    # contractor — read-only guest: documents and tickets, no repository access
    # (No access, so no repository member; an explicit repo_members grant
    # still applies)
    # -------------------------------------------------------------------------
    p1, p2 = 0, 0
    p1, p2 = apply_rule(:ticket,       p1, p2, user_actions: [ :read ], global_actions: [ :read ])
    p1, p2 = apply_rule(:kb,            p1, p2, user_actions: [ :read ], global_actions: [ :read ])
    p1, p2 = apply_rule(:sprint,       p1, p2, user_actions: [ :read ], global_actions: [ :read ])
    roles << { name: 'Contractor', description: 'Read-only access to documents and tickets. No repository access.',
               ident: TeamRole::CONTRACTOR, system_default: true, permissions_1: p1, permissions_2: p2,
               repo_access_level: RepoMember::NO_ACCESS }

    # -------------------------------------------------------------------------
    # member — docs + tickets r/w, repos read-only (Repo Viewer)
    # -------------------------------------------------------------------------
    p1, p2 = 0, 0
    p1, p2 = apply_rule(:ticket, p1, p2,
      user_actions: [ :read, :create, :modify_attr, :modify_main, :destroy ],
      global_actions: [ :read, :create ])
    p1, p2 = apply_rule(:kb, p1, p2,
      user_actions: [ :read, :create, :update, :destroy, :setting ],
      global_actions: [ :read, :create, :update ])
    p1, p2 = apply_rule(:sprint, p1, p2,
      user_actions: [ :read, :create ],
      global_actions: [ :read, :create ])
    p1, p2 = apply_rule(:member, p1, p2, user_actions: [ :read ])
    roles << { name: 'Member', description: 'Read/write access to documents and tickets. Read-only access to all repositories.',
               ident: TeamRole::MEMBER, system_default: true, permissions_1: p1, permissions_2: p2,
               repo_access_level: RepoMember::READER }

    # -------------------------------------------------------------------------
    # developer — repos + docs full r/w, no team management (Repo Developer:
    # pushes, opens and reviews pull requests, manages tags and releases)
    # -------------------------------------------------------------------------
    p1, p2 = 0, 0
    p1, p2 = apply_rule(:ticket, p1, p2,
      user_actions: [ :read, :create, :modify_attr, :modify_main, :destroy ],
      global_actions: [ :read, :create, :modify_attr, :modify_main ])
    p1, p2 = apply_rule(:kb, p1, p2,
      user_actions: [ :read, :create, :update, :destroy, :setting ],
      global_actions: [ :read, :create, :update, :destroy, :setting ])
    p1, p2 = apply_rule(:sprint, p1, p2,
      user_actions:   [ :read, :create, :update, :destroy ],
      global_actions: [ :read, :create, :update, :destroy ])
    p1, p2 = apply_rule(:member, p1, p2, user_actions: [ :read ])
    roles << { name: 'Developer', description: 'Read/write access to all repositories and documents. Cannot push to protected branches or perform team management operations.',
               ident: TeamRole::DEVELOPER, system_default: true, permissions_1: p1, permissions_2: p2,
               repo_access_level: RepoMember::DEVELOPER }

    # -------------------------------------------------------------------------
    # maintainer — developer access to every repository plus review authority
    # (Repo Maintainer): merges into protected branches (per branch
    # protection), edits / closes any pull request, edits every knowledge
    # base document and release. No repository settings, members or team
    # management.
    # -------------------------------------------------------------------------
    p1, p2 = 0, 0
    p1, p2 = apply_rule(:ticket, p1, p2,
      user_actions: [ :read, :create, :modify_attr, :modify_main, :destroy ],
      global_actions: [ :read, :create, :modify_attr, :modify_main ])
    p1, p2 = apply_rule(:kb, p1, p2,
      user_actions: [ :read, :create, :update, :destroy, :setting ],
      global_actions: [ :read, :create, :update, :destroy, :setting ])
    p1, p2 = apply_rule(:sprint, p1, p2,
      user_actions:   [ :read, :create, :update, :destroy ],
      global_actions: [ :read, :create, :update, :destroy ])
    p1, p2 = apply_rule(:member, p1, p2, user_actions: [ :read ])
    roles << { name: 'Maintainer',
               description: "Review authority over the team's repositories: edit and close other members' pull requests, delete their comments, edit every knowledge base document and release. No repository settings or team management.",
               ident: TeamRole::MAINTAINER, system_default: true, permissions_1: p1, permissions_2: p2,
               repo_access_level: RepoMember::MAINTAINER }

    # -------------------------------------------------------------------------
    # manager / owner — full content access; only the owner may change member
    # roles. The manager holds Repo Admin (every settings page, archive and
    # visibility); only the owner holds Repo Owner (delete / transfer / clear)
    # -------------------------------------------------------------------------
    [
      [ TeamRole::MANAGER, 'Manager', 'Full read/write access to all team resources and management. Cannot promote members to Manager or Owner.',
        [ :read, :add_member, :destroy, :setting ], RepoMember::ADMIN ],
      [ TeamRole::OWNER, 'Owner', 'Has all permissions within the team. There is only one Owner per team.',
        [ :read, :add_member, :destroy, :setting, :change_role ], RepoMember::OWNER ]
    ].each do |ident, name, description, member_actions, repo_access_level|
      p1, p2 = 0, 0
      TeamRoleRule::RULES[:general_function][:resources].each do |resource, types|
        p1, p2 = apply_rule(resource, p1, p2,
          user_actions:   types[:general][:rules].keys,
          global_actions: types[:global][:rules].keys)
      end
      p1, p2 = apply_rule(:member, p1, p2, user_actions: member_actions)
      p1, p2 = apply_rule(:team_setting, p1, p2,
        user_actions: TeamRoleRule::RULES[:admin_function][:resources][:team_setting][:rules].keys)
      p1, p2 = apply_rule(:team,   p1, p2, hide_actions: [ :admin ])
      roles << { name:, description:, ident:, system_default: true, permissions_1: p1, permissions_2: p2,
                 repo_access_level: }
    end

    roles
  end
end
