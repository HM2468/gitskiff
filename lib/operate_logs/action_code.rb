module OperateLogs
  module ActionCode
    # ── Ticket action codes (1000-1099)

    TICKET_CREATE                  = 1000

    # scalar attribute changes
    TICKET_SET_TOP_LEVEL           = 1001
    TICKET_CHANGE_TOP_LEVEL        = 1002
    TICKET_SET_BRANCH              = 1003
    TICKET_CHANGE_BRANCH           = 1004
    TICKET_SET_PLAN_STARTED_AT     = 1005
    TICKET_CHANGE_PLAN_STARTED_AT  = 1006
    TICKET_SET_DEADLINE            = 1007
    TICKET_CHANGE_DEADLINE         = 1008
    TICKET_CHANGE_TITLE            = 1009
    TICKET_CHANGE_DESCRIPTION      = 1010
    TICKET_SET_STARTED_AT          = 1011
    TICKET_CHANGE_STARTED_AT       = 1012
    TICKET_SET_FINISHED_AT         = 1013
    TICKET_CHANGE_FINISHED_AT      = 1014
    TICKET_CHANGE_SECURITY_HOLE    = 1015

    # belongs_to association changes
    TICKET_SET_ASSIGNEE            = 1016
    TICKET_CHANGE_ASSIGNEE         = 1017
    TICKET_CHANGE_STATE            = 1018
    TICKET_CHANGE_TYPE             = 1019
    TICKET_SET_REPO                = 1020
    TICKET_CHANGE_REPO             = 1021
    TICKET_SET_SPRINT              = 1022
    TICKET_CHANGE_SPRINT           = 1023
    TICKET_SET_PRIORITY            = 1024
    TICKET_CHANGE_PRIORITY         = 1025
    TICKET_SET_PARENT              = 1026
    TICKET_CHANGE_PARENT           = 1027

    # many-to-many / has_many changes
    TICKET_ADD_LABEL               = 1028
    TICKET_REMOVE_LABEL            = 1029
    TICKET_LINK_PR                 = 1030
    TICKET_UNLINK_PR               = 1031
    TICKET_ADD_COLLABORATOR        = 1032
    TICKET_REMOVE_COLLABORATOR     = 1033
    TICKET_LINK_COMMIT             = 1034
    TICKET_LINK_TICKET             = 1035
    TICKET_UNLINK_TICKET           = 1036
    TICKET_CHANGE_LINK_TICKET      = 1037
    TICKET_UPLOAD_ATTACH           = 1038
    TICKET_DELETE_ATTACH           = 1039
    TICKET_LINK_WIKI               = 1040
    TICKET_UNLINK_WIKI             = 1041

    # copy / lifecycle
    TICKET_COPY                    = 1042
    TICKET_COPIED                  = 1043
    TICKET_MOVE_TO_TRASH           = 1044
    TICKET_RECOVER                 = 1045

    # custom field changes
    TICKET_SET_CUSTOM_VALUE        = 1046
    TICKET_CHANGE_CUSTOM_VALUE     = 1047
    TICKET_ADD_CUSTOM_OPTION       = 1048
    TICKET_REMOVE_CUSTOM_OPTION    = 1049
    TICKET_CHANGE_CUSTOM_MULTILINE = 1050

    # ── PullRequest action codes (2000-2999)

    # PR lifecycle
    PR_CLOSE                       = 2000
    PR_REOPEN                      = 2001
    PR_MERGE                       = 2002
    PR_CHANGE_TITLE                = 2003
    PR_CHANGE_BODY                 = 2004
    PR_CHANGE_TARGET_BRANCH        = 2005
    PR_CHANGE_DRAFT                = 2006
    PR_CANCEL_DRAFT                = 2007

    # reviewer / assignee changes
    PR_SET_ASSIGNEE                = 2008
    PR_UNSET_ASSIGNEE              = 2009
    PR_RESET_ASSIGN_RESULT         = 2010
    PR_SET_CODEOWNER               = 2011
    PR_UNSET_CODEOWNER             = 2012
    PR_SET_CODEOWNER_WITH_ASSIGN   = 2013

    # review results
    PR_CHECK_PASS                  = 2014
    PR_FORCE_CHECK_PASS            = 2015
    PR_CHECK_OVER                  = 2016

    # code push
    PR_PUSH_CODE                   = 2017
    PR_FORCE_PUSH_CODE             = 2018

    # association changes
    PR_ADD_LABEL                   = 2019
    PR_REMOVE_LABEL                = 2020
    PR_LINK_TICKET                 = 2021
    PR_UNLINK_TICKET               = 2022
    PR_ADD_BLOCK_PR                = 2023
    PR_REMOVE_BLOCK_PR             = 2024

    # ── Reverse lookup: integer code → lowercased constant name ──────────────
    NAME_MAP = constants(false)
      .reject { |c| c == :NAME_MAP }
      .each_with_object({}) { |c, h|
        v = const_get(c)
        h[v] = c.to_s.downcase if v.is_a?(Integer)
      }.freeze

    def self.name_for(code)
      NAME_MAP[code]
    end
  end
end
