# encoding: utf-8

module TeamRoleRule
  extend ActiveSupport::Concern

  # ---------------------------------------------------------------------------
  # Bit layout (fixed offsets across two bigint columns)
  # Resources ordered alphabetically within each column.
  #
  # permissions_1  (bits 0–57 used, [58–62] reserved)
  #   general_function resources — 5 local + 5 global = 10 bits each
  #   (repo is last because it requires 18 bits: 9 local + 9 global)
  #   [0–9]   pull_request  general user(5) + global(5)
  #   [10–19] sprint        general user(5) + global(5)
  #   [20–29] ticket        general user(5) + global(5)
  #   [30–39] wiki          general user(5) + global(5)
  #   [40–57] repo          general user(9) + global(9);
  #           [54–55] reserved (formerly open_source / read_internal_source)
  #   [58–62] (reserved)
  #
  # permissions_2  (bits 0–28 used, [29–62] reserved)
  #   admin/resident resources — alphabetical order
  #   [0–1]   (reserved — formerly automation)
  #   [2–3]   git_lfs         2 bits (read + reserved)
  #   [4–5]   hook            2 bits (read + setting)
  #   [6–7]   info            2 bits (read + setting)
  #   [8–9]   key             2 bits (read + setting)
  #   [10–11] label_manage    2 bits (read + setting)
  #   [12]    log             1 bit  (read)
  #   [13–21] member          9 bits: bit13=read(resident), bits14–19=admin ops,
  #                            bit20 reserved (formerly add_other_team_member)
  #   [22–24] role            3 bits (read/setting/export)
  #   [25]    statistic       1 bit  (resident read)
  #   [26]    access          1 bit  (resident read, reserved)
  #   [27–28] ticket_type 2 bits (read + setting)
  #   [29]    team            1 bit  (hide: admin flag)
  #   [30–62] reserved
  # ---------------------------------------------------------------------------

  RESOURCE_OFFSETS = {
    # permissions_1 — general_function (alphabetical, repo last due to 18 bits)
    pull_request:      { col: :permissions_1, offset: 0  },
    sprint:            { col: :permissions_1, offset: 10 },
    ticket:            { col: :permissions_1, offset: 20 },
    wiki:              { col: :permissions_1, offset: 30 },
    repo:              { col: :permissions_1, offset: 40 },

    # permissions_2 — admin/resident (alphabetical)
    # offsets 0-1 formerly held the removed automation resource; kept reserved
    # so existing permission bitmaps stay valid
    git_lfs:           { col: :permissions_2, offset: 2  },
    hook:              { col: :permissions_2, offset: 4  },
    info:              { col: :permissions_2, offset: 6  },
    key:               { col: :permissions_2, offset: 8  },
    label_manage:      { col: :permissions_2, offset: 10 },
    log:               { col: :permissions_2, offset: 12 },
    member:            { col: :permissions_2, offset: 13 },
    role:              { col: :permissions_2, offset: 22 },
    statistic:         { col: :permissions_2, offset: 25 },
    access:            { col: :permissions_2, offset: 26 },
    type_name:         { col: :permissions_2, offset: 27 },
    team:              { col: :permissions_2, offset: 29 }
  }.freeze

  # member.read (resident) lives at p2[13]: value=0b1 << 13 = bit 13.
  # Admin ops share the same base offset=13: value=0b10 << 13 = bit 14, etc.
  # RESOURCE_OFFSETS[:member]=13 covers both — validate reads from offset 13,
  # and admin ops with values 0b10..0b1000000 land on bits 14–19
  # (bit 20 reserved, formerly add_other_team_member).
  ADMIN_MEMBER_OFFSET = 13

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
              # bits 14-15 formerly held the removed open_source /
              # read_internal_source permissions; kept reserved so existing
              # permission bitmaps stay valid
              read:                { value: 0b0000000100000000 },
              create:              { value: 0b0000001000000000 },
              destroy:             { value: 0b0000010000000000, rely: [ :read, :setting ] },
              pull:                { value: 0b0001000000000000, rely: :read },
              push:                { value: 0b0010000000000000, rely: :read },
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
            # value 0b10000000 (bit 20) formerly held the removed
            # add_other_team_member permission; kept reserved so existing
            # permission bitmaps stay valid
            add_member:           { value: 0b000010 },
            destroy:              { value: 0b000100 },
            setting:              { value: 0b001000 },
            change_role:          { value: 0b1000000 }
          }
        },
        log:               { rules: { read: { value: 0b01 } } },
        git_lfs:           { rules: { read: { value: 0b01 } } },
        hook:              { rules: { read: { value: 0b01 }, setting: { value: 0b10, rely: :read } } },
        key:               { rules: { read: { value: 0b01 }, setting: { value: 0b10, rely: :read } } },
        type_name:         { rules: { read: { value: 0b01 }, setting: { value: 0b10, rely: :read } } },
        label_manage:      { rules: { read: { value: 0b01 }, setting: { value: 0b10, rely: :read } } },
        info:              { rules: { read: { value: 0b01 }, setting: { value: 0b10, rely: :read } } },
        role:              { rules: { read: { value: 0b001 }, setting: { value: 0b010, rely: :read }, export: { value: 0b100, rely: :read } } }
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
