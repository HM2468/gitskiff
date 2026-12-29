package fieldextractors

import (
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

type gateBaseRequest interface {
	GetAppSession() string
}

type repositoryBasedRequest interface {
	GetRepository() *gitalypb.Repository
}

type storageBasedRequest interface {
	GetStorageName() string
}

func formatRepoRequest(repo *gitalypb.Repository) map[string]interface{} {
	if repo == nil {
		// Signals that the client did not send a repo through, which
		// will be useful for logging
		return map[string]interface{}{
			"repo": nil,
		}
	}

	return map[string]interface{}{
		"repoStorage":   repo.GetStorageName(),
		"repoPath":      repo.GetRelativePath(),
		"glRepository":  repo.GetGlRepository(),
		"glProjectPath": repo.GetGlProjectPath(),
	}
}

func formatStorageRequest(storageReq storageBasedRequest) map[string]interface{} {
	return map[string]interface{}{
		"StorageName": storageReq.GetStorageName(),
	}
}

// FieldExtractor will extract the relevant fields from an incoming grpc request
func FieldExtractor(fullMethod string, req interface{}) map[string]interface{} {
	if req == nil {
		return nil
	}

	var result map[string]interface{}

	switch req := req.(type) {
	case repositoryBasedRequest:
		result = formatRepoRequest(req.GetRepository())
	case storageBasedRequest:
		result = formatStorageRequest(req)
	}

	if result == nil {
		result = make(map[string]interface{})
	}

	if r, ok := req.(gateBaseRequest); ok {
		result["AppSession"] = r.GetAppSession()
	}

	result["fullMethod"] = fullMethod

	return result
}
