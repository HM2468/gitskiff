module OperateLogs
  module ActionCode
    # ── Ticket action codes (1000-1999) ───────────────────────────────────────

    # 1000-1099: scalar attribute changes
    TICKET_CREATE                       = 1000
    TICKET_SET_TOP_LEVEL                = 1001
    TICKET_CHANGE_TOP_LEVEL             = 1002
    TICKET_SET_PRIORITY                 = 1003
    TICKET_CHANGE_PRIORITY              = 1004
    TICKET_SET_BRANCH                   = 1005
    TICKET_CHANGE_BRANCH                = 1006
    TICKET_SET_PLAN_STARTED_AT          = 1007
    TICKET_CHANGE_PLAN_STARTED_AT       = 1008
    TICKET_SET_DEADLINE                 = 1009
    TICKET_CHANGE_DEADLINE              = 1010
    TICKET_CHANGE_TITLE                 = 1011
    TICKET_CHANGE_DESCRIPTION           = 1012
    TICKET_SET_STARTED_AT               = 1013
    TICKET_CHANGE_STARTED_AT            = 1014
    TICKET_SET_FINISHED_AT              = 1015
    TICKET_CHANGE_FINISHED_AT           = 1016
    TICKET_CHANGE_SECURITY_HOLE         = 1018

    # 1100-1199: belongs_to association changes
    TICKET_SET_ASSIGNEE                 = 1101
    TICKET_CHANGE_ASSIGNEE              = 1102
    TICKET_CHANGE_STATE                 = 1105
    TICKET_CHANGE_TYPE                  = 1106
    TICKET_SET_REPO                     = 1107
    TICKET_CHANGE_REPO                  = 1108
    TICKET_SET_SPRINT                   = 1111
    TICKET_CHANGE_SPRINT                = 1112

    # 1200-1299: many-to-many / has_many changes
    TICKET_ADD_LABEL                    = 1201
    TICKET_REMOVE_LABEL                 = 1202
    TICKET_LINK_PR                      = 1203
    TICKET_UNLINK_PR                    = 1204
    TICKET_ADD_COLLABORATOR             = 1205
    TICKET_REMOVE_COLLABORATOR          = 1206
    TICKET_LINK_COMMIT                  = 1207
    TICKET_LINK_TICKET                  = 1209
    TICKET_UNLINK_TICKET                = 1210
    TICKET_UPLOAD_ATTACH                = 1211
    TICKET_DELETE_ATTACH                = 1212
    TICKET_CHLINK_TICKET                = 1213
    TICKET_SET_PARENT                   = 1214
    TICKET_CHANGE_PARENT                = 1215
    TICKET_COPY                         = 1224
    TICKET_COPIED                       = 1225

    # 1300-1399: custom field changes
    TICKET_SET_CUSTOM_VALUE             = 1300
    TICKET_CHANGE_CUSTOM_VALUE          = 1301
    TICKET_ADD_CUSTOM_OPTION            = 1302
    TICKET_REMOVE_CUSTOM_OPTION         = 1303
    TICKET_CHANGE_CUSTOM_MULTILINE      = 1304

    # 1400-1499: workload
    TICKET_SET_LEFT_DURATION            = 1401
    TICKET_SET_REGISTERED_DURATION      = 1402
    TICKET_SET_ESTIMATED_DURATION       = 1403
    TICKET_CHANGE_LEFT_DURATION         = 1404
    TICKET_CHANGE_REGISTERED_DURATION   = 1405
    TICKET_CHANGE_ESTIMATED_DURATION    = 1406
    TICKET_ADD_WORKLOAD_DURATION        = 1407

    # 1500-1599: wiki associations
    TICKET_LINK_WIKI                    = 1501
    TICKET_UNLINK_WIKI                  = 1502

    # 1900-1999: lifecycle
    TICKET_MOVE_TO_TRASH                = 1900
    TICKET_RECOVER                      = 1901
    TICKET_MIGRATE                      = 1902
    TICKET_DESTROY                      = 1903

    # ── PullRequest action codes (2000-2999) ──────────────────────────────────

    # 2000-2019: PR lifecycle
    PR_CREATE                           = 2000
    PR_CLOSE                            = 2001
    PR_REOPEN                           = 2002
    PR_MERGE                            = 2003
    PR_CHANGE_TITLE                     = 2010
    PR_CHANGE_BODY                      = 2011
    PR_CHANGE_TARGET_BRANCH             = 2012
    PR_CHANGE_DRAFT                     = 2013
    PR_CANCEL_DRAFT                     = 2014

    # 2100-2199: reviewer / assignee changes
    PR_SET_ASSIGNEE                     = 2100
    PR_UNSET_ASSIGNEE                   = 2101
    PR_RESET_ASSIGN_RESULT              = 2102
    PR_SET_TESTER                       = 2103
    PR_UNSET_TESTER                     = 2104
    PR_RESET_TEST_RESULT                = 2105
    PR_SET_CODEOWNER                    = 2106
    PR_UNSET_CODEOWNER                  = 2107
    PR_SET_CODEOWNER_WITH_ASSIGN        = 2108

    # 2200-2299: review results
    PR_CHECK_PASS                       = 2200
    PR_FORCE_CHECK_PASS                 = 2201
    PR_CHECK_OVER                       = 2202
    PR_TEST_PASS                        = 2203
    PR_FORCE_TEST_PASS                  = 2204
    PR_REVIEW_RECHECK                   = 2205

    # 2300-2399: code push
    PR_PUSH_CODE                        = 2300
    PR_FORCE_PUSH_CODE                  = 2301

    # 2400-2499: association changes
    PR_ADD_LABEL                        = 2400
    PR_REMOVE_LABEL                     = 2401
    PR_LINK_TICKET                      = 2402
    PR_UNLINK_TICKET                    = 2403
    PR_ADD_BLOCK_PR                     = 2404
    PR_REMOVE_BLOCK_PR                  = 2405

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
