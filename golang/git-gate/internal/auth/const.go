package auth

const (
	ACCESS_SUFFIX = "/api/v1/internal/authorize/access"
	RAW_SUFFIX    = "/api/v1/internal/authorize/raw"
	BASIC_PREFIX  = "Basic "

	// Access action
	ACTION_DOWNLOAD             = "download_code"
	ACTION_DOWNLOAD_PROJECT_RAW = "download_project_raw"
	ACTION_PUSH                 = "push_code"

	// auth result cache key prefixes
	CACHE_KEY_PREFIX         = "access#"
	CACHE_PRIVATE_KEY_PREFIX = "access#private#"

	// log operate
	OPERATE_UPLOAD_PACK                  = "upload-pack"
	OPERATE_RECEIVE_PACK                 = "receive-pack"
	OPERATE_INFO_UPLOAD_PACK             = "info-upload-pack"
	OPERATE_INFO_RECEIVE_PACK            = "info-receive-pack"
	OPERATE_DOWNLOAD_ARCHIVE             = "download-archive"
	OPERATE_LFS_UPLOAD                   = "lfs-upload"
	OPERATE_LFS_DOWNLOAD                 = "lfs-download"
	OPERATE_DOWNLOAD_PROJECT_RAW_POSTFIX = "-project-raw"

	// Access command value
	UPLOADPACK    = 0 // upload-pack ssh/http protocol download code
	RECEIVEPACK   = 1 // receive-pack ssh/http protocol push code
	UPLOADARCHIVE = 2 // upload-archive, only ssh calls this
	PSEUDOARCHIVE = 3 // archive via gitaly, http only
	PSEUDORAW     = 6 // raw file via gitaly, http only

	// Access type of protocol
	ACCESS_TYPE_HTTP = "http"
)

// Result codes returned by the auth server in AccessResult.Result.
// Zero means success; the rest map onto HTTP status codes in filter().
const (
	Unauthorized     = 1
	NotFound         = 2
	AuthError        = 3
	AccessDenied     = 4
	MethodNotAllowed = 5
	RepoIsBlocked    = 6
	QuotaLimit       = 7
	RouteError       = 9
	InternalError    = 10
	RepoIsGcing      = 11
	BadRequest       = 12
	ProjectBlocked   = 15
	ProjectInvisible = 16
	NeedRedirect     = 31
)
