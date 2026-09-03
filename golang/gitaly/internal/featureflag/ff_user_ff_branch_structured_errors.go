package featureflag

// UserFFBranchStructuredErrors when enabled returns structured errors from
// UserFFBranch instead of legacy error messages in the payload of a successful
// response.
var UserFFBranchStructuredErrors = NewFeatureFlag(
	"user_ff_branch_structured_errors",
	true,
)
