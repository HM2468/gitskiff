package auth

import (
	"fmt"

	"gitgate/internal/gate"
)

// newSSHAccessContext builds an AccessContext from an SSH command
// line: `git-upload-pack <owner/repo>` and friends.
func newSSHAccessContext(authServer, ua, internalToken, action string, cmd int, argv []string, kid int64) (*AccessContext, error) {
	pwn := gate.PathNodeCanonicalize(argv[1])
	if len(pwn) == 0 {
		return nil, fmt.Errorf("Permission denied: Path '%s' is unreachable", argv[1])
	}

	return &AccessContext{
		AuthServer:    authServer,
		UA:            ua,
		InternalToken: internalToken,
		Action:        action,
		CMD:           cmd,
		KeyId:         kid,
		PathNode:      pwn,
	}, nil
}

// DecodeSSHUploadPack decodes `git-upload-pack <owner/repo>`.
func DecodeSSHUploadPack(authServer, ua, internalToken string, argv []string, kid int64) (*AccessContext, error) {
	return newSSHAccessContext(authServer, ua, internalToken, ACTION_DOWNLOAD, UPLOADPACK, argv, kid)
}

// DecodeSSHReceivePack decodes `git-receive-pack <owner/repo>`.
func DecodeSSHReceivePack(authServer, ua, internalToken string, argv []string, kid int64) (*AccessContext, error) {
	return newSSHAccessContext(authServer, ua, internalToken, ACTION_PUSH, RECEIVEPACK, argv, kid)
}

// DecodeSSHUploadArchive decodes `git-upload-archive <owner/repo>`.
func DecodeSSHUploadArchive(authServer, ua, internalToken string, argv []string, kid int64) (*AccessContext, error) {
	return newSSHAccessContext(authServer, ua, internalToken, ACTION_DOWNLOAD, UPLOADARCHIVE, argv, kid)
}
