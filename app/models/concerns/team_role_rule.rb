# encoding: utf-8

module TeamRoleRule
  extend ActiveSupport::Concern

  # ---------------------------------------------------------------------------
  # Bit layout (fixed offsets across two bigint columns)
  #
  # permissions_1  (bits 0–62, 63 bits used)
  #   [0–9]   ticket         general user(5) + global(5)
  #   [10–27] repo           general user(9) + global(9)
  #   [28–37] wiki           general user(5) + global(5)
  #   [38–42] (reserved)
  #   [43]    member.read    resident
  #   [44]    statistic.read resident
  #   [45]    access.read    resident
  #   [46–53] member admin   add/add_other/destroy/setting/change_role (8 bits)
  #   [54]    log.read
  #   [55]    (reserved)
  #   [56]    git_lfs.read
  #   [57–58] hook
  #   [59–60] key
  #   [61–62] ticket_category
  #
  # permissions_2  (bits 0–37, 26 bits reserved)
  #   [0–1]   automation
  #   [2–3]   label_manage
  #   [4–5]   info
  #   [6–8]   role   (3 bits: read/setting/export)
  #   [9–10]  emergency
  #   [11–12] (reserved)
  #   [13–16] (reserved)
  #   [17]    team (hide: admin flag)
  #   [18–27] pull_request  general user(5) + global(5)
  #   [28–37] sprint        general user(5) + global(5)
  #   [38–62] reserved
  # ---------------------------------------------------------------------------

  RESOURCE_OFFSETS = {
    ticket:            { col: :permissions_1, offset: 0  },
    repo:              { col: :permissions_1, offset: 10 },
    wiki:              { col: :permissions_1, offset: 28 },

    # resident / admin member rules share the member_rule column space:
    # resident member.read  -> col1 offset 43 (value=1, but stored shifted)
    # admin member ops      -> col1 offset 46
    # We use a single :member key covering both; validate() reads from col1.
    member:            { col: :permissions_1, offset: 43 },
    statistic:         { col: :permissions_1, offset: 44 },
    access:            { col: :permissions_1, offset: 45 },
    log:               { col: :permissions_1, offset: 54 },
    git_lfs:           { col: :permissions_1, offset: 56 },
    hook:              { col: :permissions_1, offset: 57 },
    key:               { col: :permissions_1, offset: 59 },
    ticket_category: { col: :permissions_1, offset: 61 },
    automation:        { col: :permissions_2, offset: 0  },
    label_manage:      { col: :permissions_2, offset: 2  },
    info:              { col: :permissions_2, offset: 4  },
    role:              { col: :permissions_2, offset: 6  },
    team:              { col: :permissions_2, offset: 17 },
    pull_request:      { col: :permissions_2, offset: 18 },
    sprint:            { col: :permissions_2, offset: 28 }
  }.freeze

  # resident member.read lives at col1[43], admin member ops live at col1[46].
  # Both are part of the :member resource but at different sub-offsets within
  # the same column.  We store them contiguously starting at offset 43:
  #   bit 43 (value 0b1)         = resident read
  #   bit 44 = statistic.read    (separate resource)
  #   bit 45 = access.read       (separate resource)
  #   bits 46-53 (values 0b10..0b10000000) = admin member ops
  # The :member RESOURCE_OFFSETS entry uses offset=43 so value=0b1 maps to bit43,
  # and the admin member values (0b10, 0b100, ...) map to bits 44+.
  # BUT statistic(44) and access(45) sit in between — so we give admin member
  # its own explicit offset: 46, and resident member: 43.
  # validate() uses RESOURCE_OFFSETS to pick col+offset per resource.
  # admin member resource key in admin_function is also :member, so we need
  # a separate offset.  Solution: admin_function member uses offset 46 and
  # resident member uses offset 43.  We encode this via the :admin_offset key.
  ADMIN_MEMBER_OFFSET = 46

  RULES = {
    general_function: {
      resources: {
        ticket: {
          switch: 'general.read',
          general: {
            rules: {
              read:        { value: 0b00001 },
              create:      { value: 0b00010 },
              modify_attr: { value: 0b00100 },
              modify_main: { value: 0b01000 },
              destroy:     { value: 0b10000 }
            }
          },
          global: {
            rules: {
              read:        { value: 0b0000100000 },
              create:      { value: 0b0001000000 },
              modify_attr: { value: 0b0010000000, rely: :read },
              modify_main: { value: 0b0100000000, rely: :read },
              destroy:     { value: 0b1000000000, rely: :read }
            }
          }
        },
        repo: {
          switch: 'general.read',
          general: {
            rules: {
              read:     { value: 0b0000001 },
              create:   { value: 0b0000010 },
              destroy:  { value: 0b0000100, rely: :setting },
              pull:     { value: 0b0010000 },
              push:     { value: 0b0100000 },
              merge_pr: { value: 0b10000000000000000 },
              setting:  { value: 0b0001000 }
            }
          },
          global: {
            rules: {
              read:                { value: 0b0000000100000000 },
              create:              { value: 0b0000001000000000 },
              destroy:             { value: 0b0000010000000000, rely: [ :read, :setting ] },
              pull:                { value: 0b0001000000000000, rely: :read },
              push:                { value: 0b0010000000000000, rely: :read },
              open_source:         { value: 0b0100000000000000, rely: [ :read, :setting ] },
              read_internal_source: { value: 0b1000000000000000 },
              merge_pr:            { value: 0b100000000000000000, rely: :read },
              setting:             { value: 0b0000100000000000, rely: :read }
            }
          }
        },
        wiki: {
          switch: 'general.read',
          general: {
            rules: {
              read:    { value: 0b00001 },
              create:  { value: 0b00010 },
              update:  { value: 0b00100 },
              destroy: { value: 0b01000 },
              setting: { value: 0b10000 }
            }
          },
          global: {
            rules: {
              read:    { value: 0b0000100000 },
              create:  { value: 0b0001000000 },
              update:  { value: 0b0010000000, rely: :read },
              destroy: { value: 0b0100000000, rely: :read },
              setting: { value: 0b1000000000, rely: :read }
            }
          }
        },
        pull_request: {
          switch: 'general.read',
          general: {
            rules: {
              read:   { value: 0b00001 },
              create: { value: 0b00010 },
              modify: { value: 0b00100, rely: :read },
              merge:  { value: 0b01000, rely: :read },
              close:  { value: 0b10000, rely: :read }
            }
          },
          global: {
            rules: {
              read:   { value: 0b0000100000 },
              create: { value: 0b0001000000 },
              modify: { value: 0b0010000000, rely: :read },
              merge:  { value: 0b0100000000, rely: :read },
              close:  { value: 0b1000000000, rely: :read }
            }
          }
        },
        sprint: {
          switch: 'general.read',
          general: {
            rules: {
              read:    { value: 0b00001 },
              create:  { value: 0b00010 },
              update:  { value: 0b00100, rely: :read },
              destroy: { value: 0b01000, rely: :read },
              setting: { value: 0b10000, rely: :read }
            }
          },
          global: {
            rules: {
              read:    { value: 0b0000100000 },
              create:  { value: 0b0001000000 },
              update:  { value: 0b0010000000, rely: :read },
              destroy: { value: 0b0100000000, rely: :read },
              setting: { value: 0b1000000000, rely: :read }
            }
          }
        }

      }
    },
    resident_function: {
      resources: {
        member:    { rules: { read: { value: 0b1 } } },
        statistic: { rules: { read: { value: 0b1 } } },
        access:    { rules: { read: { value: 0b1 } } }
      }
    },
    admin_function: {
      resources: {
        member: {
          rules: {
            add_member:           { value: 0b000010 },
            add_other_team_member: { value: 0b10000000 },
            destroy:              { value: 0b000100 },
            setting:              { value: 0b001000 },
            change_role:          { value: 0b1000000 }
          }
        },
        log:               { rules: { read: { value: 0b01 } } },
        git_lfs:           { rules: { read: { value: 0b01 } } },
        hook:              { rules: { read: { value: 0b01 }, setting: { value: 0b10, rely: :read } } },
        key:               { rules: { read: { value: 0b01 }, setting: { value: 0b10, rely: :read } } },
        ticket_category: { rules: { read: { value: 0b01 }, setting: { value: 0b10, rely: :read } } },
        automation:        { rules: { read: { value: 0b01 }, setting: { value: 0b10 } } },
        label_manage:      { rules: { read: { value: 0b01 }, setting: { value: 0b10, rely: :read } } },
        info:              { rules: { read: { value: 0b01 }, setting: { value: 0b10, rely: :read } } },
        role:              { rules: { read: { value: 0b001 }, setting: { value: 0b010, rely: :read }, export: { value: 0b100, rely: :read } } },
      }
    },
    hide_function: {
      resources: {
        team: { rules: { admin: { value: 0b01 } } }
      }
    }
  }.freeze

  # Returns [col_name, offset] for a given resource symbol.
  # admin_function :member uses ADMIN_MEMBER_OFFSET; resident :member uses offset 43.
  def self.column_and_offset_for(resource)
    entry = RESOURCE_OFFSETS[resource.to_sym]
    raise ArgumentError, "Unknown resource: #{resource}" unless entry
    [ entry[:col], entry[:offset] ]
  end

  # Folds all legacy *_rule columns on +role+ into [permissions_1, permissions_2].
  # Used only by the migration; called before the old columns are dropped.
  def self.fold_rule_columns(role)
    p1 = 0
    p2 = 0

    RESOURCE_OFFSETS.each do |resource, entry|
      # Map resource to its legacy column name
      legacy_col = case resource
                   when :team      then :team_rule
                   when :statistic then :statistic_rule
                   when :access    then :access_rule
                   else :"#{resource}_rule"
                   end

      next unless role.class.column_names.include?(legacy_col.to_s)
      raw = role.read_attribute(legacy_col).to_i
      next if raw == 0

      if entry[:col] == :permissions_1
        p1 |= (raw << entry[:offset])
      else
        p2 |= (raw << entry[:offset])
      end
    end

    # admin_function member ops are stored in the same legacy member_rule column
    # but need to be shifted to ADMIN_MEMBER_OFFSET (46) in permissions_1.
    # However resident member.read (bit 0b1) goes to offset 43, and admin ops
    # (bits 0b10..0b10000000) go to offset 46.  fold_rule_columns reads the
    # whole member_rule value and shifts it to offset 43, which already places
    # bit 0 at col1[43] and bits 1-7 at col1[44-50].  But col1[44] is
    # statistic.read and col1[45] is access.read.
    #
    # To avoid collision we shift the admin bits (value & ~0b1) to ADMIN_MEMBER_OFFSET
    # and the resident read bit (value & 0b1) to offset 43 separately.
    member_raw = role.read_attribute(:member_rule).to_i
    resident_read = member_raw & 0b1
    admin_ops     = member_raw & ~0b1
    # Clear whatever fold_rule_columns already wrote for :member (offset 43)
    p1 &= ~(0xFF << 43)
    p1 |= (resident_read << 43)
    p1 |= (admin_ops << ADMIN_MEMBER_OFFSET)

    [ p1, p2 ]
  end
end
